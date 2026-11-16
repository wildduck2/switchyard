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
    note: Clang accepts GCC's extended asm syntax; this page notes the corners where they differ.
---

Reading assembly is the main skill of this module, but now and then you need to write
one instruction the compiler will not emit on its own: a special register, a carry flag,
an atomic the language has no operator for. **Inline assembly** lets you place that
instruction inside a C function and hand it your variables. GCC's and Clang's
**extended asm** is the form worth learning, because it binds the assembly to C values
through explicit lists instead of guessing, so the optimizer can still schedule around
it.

One surprise first: inline asm is written in **AT&T syntax** by default (source before
destination, `%` on registers), the opposite of the Intel syntax cy-asm prints for
reading. That is a historical quirk of the GNU toolchain. Keep the two notations
straight: you read Intel, you write AT&T.

## The shape of an extended asm statement

An extended asm statement has up to four colon-separated parts:

```text
__asm__ ( "instructions"
          : outputs        // operands the asm writes
          : inputs         // operands the asm reads
          : clobbers );    // registers/flags the asm destroys that are not listed above
```

Each operand is a **constraint** string plus a C expression. `"=r"(x)` means "an
output (`=`) in some general register (`r`), bound to `x`." `"r"(y)` means "an input in
some register, the value of `y`." Inside the template, `%0` is the first operand, `%1`
the second, and so on, counting outputs then inputs. The **clobber list** names anything
the instruction changes that you did not declare, so the compiler does not assume it
survived; `"cc"` means the instruction changes the condition flags.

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

Read the template `addq %2, %1`: in AT&T, `addq src, dst` does `dst += src`, so this is
`r += b`. The constraint `"0"(a)` ties operand 1 to operand 0, which means `r` starts
out holding `a`; then adding `b` leaves `a + b` in `r`. The `"cc"` clobber is there
because `addq` updates the carry and zero flags, and the compiler must know not to trust
the old flags afterward.

```console
$ ./prog
add_asm(40, 2) = 42
high_product(2^40, 2^40) = 65536
```

That output is real: the function ran and returned `42`. Inline asm is not a comment or
a hint; those bytes executed.

## Pinning an operand to a named register

Some instructions demand a particular register. `mulq` multiplies `rax` by its operand
and writes the 128-bit product to the pair `rdx:rax` (high half in `rdx`, low half in
`rax`). You cannot ask for "any register" here; you must name `rax` and `rdx`, which is
what the single-letter constraints `a` and `d` do:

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

`high_product(2^40, 2^40)` is the top 64 bits of `2^80`, which is `2^16 = 65536`, and
the captured output above confirms it. The constraints `"=d"` and `"=a"` force the
outputs into `rdx` and `rax`; `"a"(a)` puts `a` where `mulq` expects it. This is the
pattern whenever an instruction has fixed register operands: name them with the
constraint letters rather than hoping the compiler picks right.

```quiz
id: constraint-meaning
question: "In `__asm__ (\"addq %2, %1\" : \"=r\"(r) : \"0\"(a), \"r\"(b) : \"cc\")`, what does the `\"0\"(a)` constraint do?"
options:
  - text: It makes input a share the same register as output operand 0 (r), so r starts holding a.
    correct: true
    why: A digit constraint ties an operand to an earlier one, forcing them into the same register.
  - text: It passes the literal value 0 instead of a.
    why: The 0 names operand 0, not the number zero; a is still the value supplied.
  - text: It marks a as the zeroth clobbered register.
    why: Clobbers go in the fourth section; "0" in the input list is a matching constraint to operand 0.
  - text: It is a syntax error.
    why: A digit matching constraint is valid and common; it ties two operands to one register.
explain: "A digit constraint such as `\"0\"` ties that operand to the operand with that number. Here input `a` is forced into the same register as output `r`, so `r` begins equal to `a` before `addq` adds `b`."
```

```quiz
id: trace-clobber
question: An extended asm statement runs `addq` but omits the `"cc"` clobber. What is the risk?
options:
  - text: The compiler may assume the flags are unchanged and reuse a stale condition from before the asm.
    correct: true
    why: addq modifies the flags; without declaring cc, the compiler can wrongly rely on their old value.
  - text: The program will fail to compile.
    why: It compiles; the bug is a silent, wrong result if the compiler trusts the clobbered flags.
  - text: The addition will produce the wrong sum.
    why: The sum in the named register is correct; the hazard is the flags, not the arithmetic result.
  - text: Nothing; cc is always implied.
    why: cc is not implied for extended asm; you must list it when the instruction touches the flags.
explain: Without `"cc"`, the compiler may believe the flags survived the asm and act on a stale comparison. Declaring the clobber tells it the flags were destroyed.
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

  Both checks run the functions, so correct constraints are the whole task.
hints:
  - "For the add, tie the input to the output with a `\"0\"` matching constraint, and clobber `\"cc\"`."
  - "For the multiply, name the registers: `\"=d\"` and `\"=a\"` for the outputs, `\"a\"` for the input in rax."
  - "Inline asm is AT&T syntax: `addq src, dst` means `dst += src`."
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
      cy-test /home/learner/lab/c-and-assembly/asmops <<'C'
      #include <cy/assert.h>
      #include "asmops.h"
      CY_TEST(add){ CY_ASSERT_EQ(add_asm(40, 2), 42); CY_ASSERT_EQ(add_asm(-5, 5), 0); }
      C
    expect: ok
  - name: high_product returns the top 64 bits
    run: |
      cy-test /home/learner/lab/c-and-assembly/asmops <<'C'
      #include <cy/assert.h>
      #include "asmops.h"
      CY_TEST(mul){ CY_ASSERT_EQ(high_product(1UL<<40, 1UL<<40), 65536UL); CY_ASSERT_EQ(high_product(0, 123), 0UL); }
      C
    expect: ok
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
  gcc -std=c23 -Wall -Wextra main.c asmops.c -o prog && ./prog
```

````mistakes
The clobber list is checked, and a name that is not a real register is a hard error:

```console
$ gcc -std=c23 -c badasm.c -o /dev/null
badasm.c: In function 'f':
badasm.c:1:25: error: unknown register name 'nonsense' in 'asm'
    1 | long f(long a){ long r; __asm__("movq %1, %0":"=r"(r):"r"(a):"rax","nonsense"); return r; }
      |                         ^~~~~~~
```

The subtler mistake is the opposite: a clobber you *leave out*. If your instruction
writes a register the compiler was using (say you hard-code `rcx` in the template but do
not list it as clobbered), nothing fails at compile time; the program just computes the
wrong answer when the compiler reuses the value it thought was safe. When you name a
register in the template, declare it, in the output list if it carries a result, in the
clobber list otherwise. Prefer letting the compiler choose registers with `"r"` so there
is nothing to forget.
````
